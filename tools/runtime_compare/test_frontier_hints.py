"""Prior public scalar hints never grant a path or an old verdict."""
from contextlib import redirect_stderr, redirect_stdout
from copy import deepcopy
from io import StringIO
import json
import subprocess
import unittest
from unittest.mock import patch

from compare import Refused
from frontier_hints import (fetch_hints, from_log, parse_hints, encode_hints, select_hints,
                            gh_get, main, SourceUnverified, REPO, OWNER, WORKFLOW, WORKFLOW_NAME)
import test_compare


def envelope(comparison):
    # Generated owner-shaped scalar only: not stock runtime evidence.
    comparison = json.loads(json.dumps(comparison))
    comparison["profile"] = "hy_live_control_identity_exploration"
    return {"comparison": comparison, "native": {
        "admission": "live_control_identity", "catalog_complete": False, "scope":"semantic_state_only",
        "media_comparison":"not_run", "physical_host_attribution":"not_run",
        "exploration_budget": {"max_edges": 64, "max_depth": 8, "fair_branches": True,
                               "time_budget_seconds":1200}}}


STAMP = b"2026-01-01T00:00:00.1234567Z "
ID = "123456"
JOB = 987
SHA = "a" * 40


def report_log(report):
    return STAMP + json.dumps(report, separators=(",", ":")).encode("ascii") + b"\n"


class FrontierHintsTests(unittest.TestCase):
    def report(self):
        comparison = {"profile": "unused", "status": "not_run", "results": [
            {"path": [], "status": "pass", "first": None},
            {"path": ["open_a"], "status": "pass", "first": None},
            {"path": ["open_b"], "status": "not_run", "first": {"kind": "action_catalog_incomplete"},
             "action_window_status": "pass"},
            {"path": ["open_a", "known"], "status": "pass", "first": None},
            {"path": ["open_b", "blocked"], "status": "not_run", "first": {"kind": "explore_view"}}],
            "frontier": [
                {"path": ["open_a", "new_a"], "kind": "edge_limit"},
                {"path": ["open_b", "new_b"], "kind": "edge_limit"},
                {"path": ["open_b", "known"], "kind": "edge_limit"},
                {"path": ["open_a", "known", "new_c"], "kind": "time_limit"},
                {"at": ["open_b", "blocked"], "kind": "blocked_branch"},
                {"at": ["open_b"], "kind": "unsupported_action", "count": 2},
                {"path": ["open_a", "unsupported"], "kind": "unsupported_action", "side": "right"}]}
        return envelope(comparison)

    def source(self, report=None):
        owner, repo = {"login": OWNER}, {"full_name": REPO}
        run = {"id": int(ID), "name": WORKFLOW_NAME, "path": WORKFLOW,
               "event": "workflow_dispatch", "head_branch": "main", "status": "completed",
               "conclusion": "failure", "actor": owner, "triggering_actor": owner,
               "repository": repo, "head_repository": repo, "head_sha": SHA, "run_attempt": 1}
        job = {"id": JOB, "name": "capture", "run_id": int(ID), "head_sha": SHA,
               "status": "completed", "conclusion": "failure", "run_attempt": 1}
        return run, {"total_count": 1, "jobs": [job]}, report_log(report or self.report())

    def check_source(self, run, listing, log):
        prefix = f"repos/{REPO}/actions"
        responses = {f"{prefix}/runs/{ID}": json.dumps(run).encode(),
                     f"{prefix}/runs/{ID}/jobs?per_page=100": json.dumps(listing).encode(),
                     f"{prefix}/jobs/{JOB}/logs": log}
        calls = []
        def get(path):
            calls.append(path)
            return responses[path]
        return fetch_hints(ID,get), calls

    def test_read_only_exact_job_and_diverse_novel_paths(self):
        run, jobs, log = self.source()
        expected = (("open_a","new_a"), ("open_b","new_b"), ("open_a","known","new_c"))
        hints, calls = self.check_source(run,jobs,log)
        self.assertEqual(hints,expected)
        self.assertEqual(len(calls),3)
        self.assertTrue(calls[-1].endswith(f"/jobs/{JOB}/logs"))
        self.assertEqual(parse_hints(encode_hints(hints)),hints)
        # A different already covered identity is still a legal continuation
        # once no genuinely novel endings remain.
        report = self.report()
        report["comparison"]["frontier"] = [report["comparison"]["frontier"][2]]
        self.assertEqual(select_hints(report),(("open_b","known"),))

    def test_wrong_owner_repo_job_or_unfinished_run_refuses_before_reading_log(self):
        for key, bad in (("event","pull_request"),("name","other"),("path","other.yml"),
                         ("head_branch","branch"),("status","in_progress"),("conclusion","cancelled"),
                         ("actor",{"login":"other"}),("triggering_actor",{"login":"other"}),
                         ("repository",{"full_name":"other"}),("head_repository",{"full_name":"other"})):
            with self.subTest(key=key):
                run, jobs, log = self.source()
                run[key]=bad
                with self.assertRaises(Refused):
                    self.check_source(run,jobs,log)
        for key, bad in (("name","other"),("run_id",1),("head_sha","b"*40),
                         ("status","in_progress"),("run_attempt",2),("conclusion","cancelled"),("id",0)):
            with self.subTest(job=key):
                run,jobs,log=self.source()
                jobs["jobs"][0][key]=bad
                with self.assertRaises(Refused):
                    self.check_source(run,jobs,log)
        for fault in ("duplicate_capture","missing_page"):
            run,jobs,log=self.source()
            if fault=="duplicate_capture":
                jobs["jobs"].append(deepcopy(jobs["jobs"][0]))
                jobs["total_count"]=2
            else:
                jobs["total_count"]=2
            with self.assertRaises(Refused):
                self.check_source(run,jobs,log)
        for bad in ("0","-1","1.2","3/other","4\n5"):
            get=lambda _: self.fail("invalid run ID opened the API")
            with self.assertRaises(Refused):
                fetch_hints(bad,get)

    def test_exact_transport_phases_do_not_echo_stderr_or_response_content(self):
        # The public GitHub REST job log is BOM/CRLF timestamped plain text;
        # a failed authenticated request never yields an admissible frontier.
        run, jobs, log = self.source()
        payloads = [json.dumps(run).encode(), json.dumps(jobs).encode(),
                    b"\xef\xbb\xbf" + STAMP + b"\x1b[36;1mgenerated colour status\x1b[0m\r\n"
                    + log.replace(b"\n", b"\r\n")]
        prefix = f"repos/{REPO}/actions"
        paths = [f"{prefix}/runs/{ID}", f"{prefix}/runs/{ID}/jobs?per_page=100",
                 f"{prefix}/jobs/{JOB}/logs"]
        def simulated_request(*args, **kwargs):
            self.assertEqual(args[0][:4], ["gh", "api", "--method", "GET"])
            self.assertEqual(kwargs["stdout"], subprocess.PIPE)
            self.assertEqual(kwargs["stderr"], subprocess.PIPE)
            self.assertTrue(kwargs["check"])
            index = paths.index(args[0][4])
            self.assertEqual(args[0][5:], ["--allow-escape-sequences"] if index == 2 else [])
            return subprocess.CompletedProcess(args[0], 0, stdout=payloads[index], stderr=b"")
        with patch("frontier_hints.subprocess.run", side_effect=simulated_request):
            self.assertEqual(fetch_hints(ID, gh_get), self.check_source(run,jobs,log)[0])
        for index, phase in enumerate(("run_request", "jobs_request", "log_request")):
            for problem, reason in ((subprocess.CalledProcessError(1, ["synthetic argv"],
                                     stderr=b"synthetic response (HTTP 403)\r\n"), "gh_reported_http_403"),
                                    (subprocess.CalledProcessError(1, ["synthetic argv"],
                                     stderr=b"unrecognized synthetic response"), "command_failed"),
                                    (subprocess.TimeoutExpired(["synthetic argv"], 45), "timeout")):
                with self.subTest(phase=phase,reason=reason):
                    def fetch(path):
                        i = paths.index(path)
                        if i == index:
                            raise problem
                        return payloads[i]
                    stdout, stderr = StringIO(), StringIO()
                    with patch("frontier_hints.fetch_hints", side_effect=lambda value: fetch_hints(value, fetch)), \
                         redirect_stdout(stdout), redirect_stderr(stderr):
                        self.assertEqual(main([ID]), 2)
                    self.assertEqual(stdout.getvalue(), "")
                    self.assertEqual(stderr.getvalue(),
                                     f"HY_FRONTIER_HINTS=SOURCE_UNVERIFIED phase={phase} reason={reason}\n")

    def test_source_record_and_contract_fail_closed_at_exact_phase(self):
        run, jobs, log = self.source()
        raw = [json.dumps(run).encode(), json.dumps(jobs).encode(), log]
        wrong_run = {**run, "head_branch": "unowned"}
        wrong_job = deepcopy(jobs)
        wrong_job["jobs"][0]["run_attempt"] = 2
        wrong_report = self.report()
        wrong_report["comparison"]["profile"] = "entis_not_hy"
        for index, bad, phase in ((0, b"not json", "run_json"),
                                  (0,json.dumps(wrong_run).encode(),"run_contract"),
                                  (1,b"not json","jobs_json"),
                                  (1,json.dumps(wrong_job).encode(),"jobs_contract"),
                                  (2,b"\xff","log_decode"),(2,b"not a record","scalar_record"),
                                  (2,log+log,"scalar_record"),
                                  (2,report_log(wrong_report),"scalar_contract")):
            with self.subTest(phase=phase):
                responses = list(raw)
                responses[index] = bad
                observed = []
                def fetch(path):
                    observed.append(path)
                    return responses[len(observed)-1]
                with self.assertRaises(SourceUnverified) as error:
                    fetch_hints(ID, fetch)
                self.assertEqual(error.exception.phase, phase)
                self.assertEqual(len(observed), index + 1)

    def test_closed_partial_media_exposes_semantic_novelty_without_starving_retries(self):
        # Same closed endpoint can have media gaps and must never become a
        # pass. A source-side blocked path with a similar ending is *not*
        # already reached. Only ordering and a bounded set of hints change.
        def partial(path, marker="hy.audio.optional"):
            return {"path":path,"status":"not_run","first":{"kind":"explore_media_coverage"},
                    "action_window_status":"not_run",
                    "domain_coverage":{"status":"partial","entries":[
                        {"event":marker,"left":"unverified","right":"observed"}]}}
        report=envelope({"profile":"unused","status":"not_run","results":[
            {"path":[],"status":"pass","first":None},
            partial(["open_a"]),partial(["open_b"]),partial(["open_a","known"]),
            {"path":["open_b","not_reached"],"status":"not_run","first":{"kind":"explore_view"}}],
            "frontier":[{"path":["open_a","open_b"],"kind":"edge_limit"},
                        {"path":["open_b","open_a"],"kind":"edge_limit"},
                        {"path":["open_b","known"],"kind":"edge_limit"},
                        {"path":["open_a","known","open_b"],"kind":"edge_limit"},
                        *[{"path":[root,ending],"kind":"edge_limit"}
                          for root in ("open_a","open_b") for ending in
                          ["fresh_0","fresh_1","fresh_2","fresh_3","fresh_4","fresh_5","not_reached"]
                          if ending!="not_reached" or root!="open_b"],
                        {"at":["open_b","not_reached"],"kind":"blocked_branch"}]})
        before=deepcopy(report)
        chosen=select_hints(report)
        retry={"open_a","open_b","known"}
        novel={"fresh_0","fresh_1","fresh_2","fresh_3","fresh_4","fresh_5","not_reached"}
        self.assertEqual(report,before) # No verdict or old proof was updated.
        self.assertEqual({p[-1] for p in chosen[:3]} & retry,set())
        self.assertIn(chosen[3][-1],retry)
        self.assertEqual({p[-1] for p in chosen if p[-1] in novel},novel)
        first_novel=[p[-1] for p in chosen if p[-1] in novel][:len(novel)]
        self.assertEqual(len(set(first_novel)),len(novel)) # one first per end
        self.assertTrue({"open_a","open_b"}.issubset({p[0] for p in chosen if p[-1] in retry}))
        self.assertIn(("open_a","not_reached"),chosen)
        self.assertNotIn(("open_b","not_reached"),chosen)
        # Once new endings are exhausted, incomplete ones still get
        # different actual parent contexts, never a fabricated closure.
        report["comparison"]["frontier"]=[r for r in report["comparison"]["frontier"]
            if "path" not in r or r["path"][-1] in retry]
        retried=select_hints(report)
        self.assertEqual(set(retried),{("open_a","open_b"),("open_b","open_a"),
            ("open_b","known"),("open_a","known","open_b")})

    def test_large_novel_frontier_reserves_every_fourth_hint_for_partial_media(self):
        def partial(path):
            return {"path":path,"status":"not_run","first":{"kind":"explore_media_coverage"},
                    "action_window_status":"not_run",
                    "payload_coverage":{"status":"not_run","reason":"unaligned_occurrences"}}
        report=envelope({"profile":"unused","status":"not_run","results":[
            {"path":[],"status":"pass","first":None},partial(["alpha"]),partial(["beta"]),
            partial(["alpha","same"]),{"path":["beta","same"],"status":"pass","first":None}],
            "frontier":[*[{"path":[root,"fresh_%02d"%i],"kind":"edge_limit"}
                          for root in ("alpha","beta") for i in range(24)],
                        *[{"path":[root,ending],"kind":"edge_limit"}
                          for root in ("alpha","beta") for ending in ("alpha","beta")],
                        {"path":["alpha","same","same"],"kind":"edge_limit"},
                        {"path":["beta","same","same"],"kind":"edge_limit"}]})
        hints=select_hints(report)
        self.assertEqual(len(hints),16)
        self.assertEqual([i for i,p in enumerate(hints) if not p[-1].startswith("fresh_")],[3,7,11,15])
        self.assertEqual(len({p[-1] for p in hints if p[-1].startswith("fresh_")}),12)
        # A fully verified same name in one context must not remove a
        # separately closed unknown-media context from retry priorities.
        self.assertIn("same", {p[-1] for p in hints if not p[-1].startswith("fresh_")})
        self.assertEqual(len(set(hints)),16)

    def test_complete_catalog_closed_media_rows_receive_fair_prior_hints(self):
        # Actual shared explorer output from independent generated peers:
        # the complete catalog emits no action_window_status, while its
        # closed domains and payload fields still prove a media-only gap.
        graph = {"shelf": {"alpha": "a", "beta": "b"}, "done": {}}
        for node in ("a", "b"):
            graph[node] = {name: "done" for name in ("alpha", "beta",
                *(f"{node}_fresh_{i:02d}" for i in range(80)))}
        gaps = {("right", node, name): ("domain" if name == "alpha" else "payload")
                for node in ("shelf", "a", "b") for name in ("alpha", "beta")}
        source = test_compare.CoveragePriorityTests()
        options = dict(measured=True, gaps=gaps, max_edges=64, max_depth=8,
            fair_branches=True, continuous=True,
            optional_event_domains={"fixture.media_done": ("fixture.sample",)},
            aligned_payload_keys={"fixture.sample": ("origin",)},
            unverified_payload_fields={"fixture.sample": ("value",)})
        comparison = source.run_graph(graph, **options)
        report = envelope(comparison)
        report["native"]["catalog_complete"] = True
        rows = {tuple(row["path"]): row for row in report["comparison"]["results"]}
        self.assertEqual(len(rows), 65)
        self.assertFalse(any("extra_action_check" in row or "action_window_status" in row
                             for row in rows.values()))
        self.assertEqual(rows[("alpha",)]["status"], "not_run")
        self.assertEqual(rows[("alpha",)]["domain_coverage"]["status"], "partial")
        self.assertEqual(rows[("beta",)]["status"], "not_run")
        self.assertEqual(rows[("beta",)]["payload_coverage"]["status"], "partial")
        before = deepcopy(report)
        chosen = select_hints(report)
        retry = {("alpha", "alpha"), ("alpha", "beta"), ("beta", "beta")}
        self.assertEqual(len(chosen), 16)
        self.assertEqual([i for i, p in enumerate(chosen) if p in retry], [3, 7, 11])
        self.assertEqual(set(chosen) & retry, retry)
        self.assertEqual(len({p[-1] for p in chosen if p not in retry}), 13)
        self.assertTrue(set(chosen).issubset({tuple(row["path"]) for row in report["comparison"]["frontier"]}))
        self.assertEqual(report, before)

        # A failed retained close emits no coverage markers. It must not
        # be treated as reached or allow fabricated retry evidence.
        failed = envelope(source.run_graph(graph, no_close=(("alpha",),), **options))
        failed["native"]["catalog_complete"] = True
        failed_row = next(row for row in failed["comparison"]["results"] if row["path"] == ["alpha"])
        self.assertIn({"at": ["alpha"], "kind": "blocked_branch"}, failed["comparison"]["frontier"])
        self.assertNotIn("domain_coverage", failed_row)
        self.assertNotIn("action_window_status", failed_row)
        self.assertTrue(all(path[0] != "alpha" for path in select_hints(failed)))
        for key, value in (("domain_coverage", rows[("alpha",)]["domain_coverage"]),
                           ("payload_coverage", rows[("beta",)]["payload_coverage"])):
            with self.subTest(marker=key):
                failed_row[key] = value
                with self.assertRaises(Refused):
                    select_hints(failed)
                del failed_row[key]
        for key in ("domain_coverage", "payload_coverage"):
            with self.subTest(malformed=key):
                malformed = deepcopy(report)
                partial_row = next(row for row in malformed["comparison"]["results"] if key in row)
                partial_row[key] = {"status": "partial", "entries": []}
                with self.assertRaises(Refused):
                    select_hints(malformed)

    def test_partial_media_markers_and_closed_path_disagreement_fail_closed(self):
        report=self.report()
        row=report["comparison"]["results"][1]
        row.update(status="not_run",first={"kind":"explore_media_coverage"},
                   action_window_status="not_run",domain_coverage={"status":"partial","entries":[
            {"event":"hy.audio.optional","left":"unverified","right":"observed"}]})
        self.assertTrue(select_hints(report))
        for bad in ({"status":"partial","entries":[]},
                    {"status":"partial","entries":[{"event":"hy.audio.optional","left":"observed","right":"observed"}]},
                    {"status":"partial","entries":[{"event":"invalid\n","left":"unverified","right":"observed"}]},
                    {"status":"partial","entries":[{"event":"hy.audio.optional","left":"absent","right":"observed"}]}):
            with self.subTest(bad=bad):
                malformed=deepcopy(report)
                malformed["comparison"]["results"][1]["domain_coverage"]=bad
                with self.assertRaises(Refused):
                    select_hints(malformed)
        payload=deepcopy(report)
        row=payload["comparison"]["results"][1]
        del row["domain_coverage"]
        row["payload_coverage"]={"status":"not_run","reason":"unaligned_occurrences"}
        self.assertTrue(select_hints(payload))
        row["payload_coverage"]={"status":"not_run","reason":"arbitrary"}
        with self.assertRaises(Refused):select_hints(payload)
        blocked=deepcopy(report)
        row=blocked["comparison"]["results"][-1]
        row.update(action_window_status="not_run",domain_coverage={
            "status":"partial","entries":[{"event":"hy.audio.optional","left":"unverified","right":"observed"}]})
        with self.assertRaises(Refused):select_hints(blocked)

    def test_injected_or_malformed_scalar_never_supplies_hints(self):
        valid=report_log(self.report())
        for bad in (valid+valid,b"echo "+valid,
                    STAMP+b"\x1b[36;1m"+valid[len(STAMP):]+b"\x1b[0m",
                    STAMP+b'{"comparison":{},"comparison":{},"native":{}}\n'):
            with self.assertRaises(Refused):
                from_log(bad)
        report=self.report()
        for fault in ("wrong_profile","old_pass","bad_path","duplicate","wrong_parent",
                      "wrong_budget","wrong_scope","unknown_as_pass","blocked_parent",
                      "pass_as_blocked","sole_blocked","cleanup_failure"):
            with self.subTest(fault=fault):
                value=deepcopy(report)
                comparison=value["comparison"]
                if fault=="wrong_profile":
                    comparison["profile"]="entis_unrelated"
                elif fault=="old_pass":
                    comparison["status"]="pass"
                elif fault=="bad_path":
                    comparison["frontier"][0]["path"]=["open_a","evil\nline"]
                elif fault=="duplicate":
                    comparison["frontier"].append(comparison["frontier"][0])
                elif fault=="wrong_parent":
                    comparison["frontier"][0]["path"]=["not_observed","new_a"]
                elif fault=="wrong_budget":
                    value["native"]["exploration_budget"]["max_edges"]=1
                elif fault=="wrong_scope":
                    value["native"]["scope"]="unrelated"
                elif fault=="unknown_as_pass":
                    comparison["results"][1]["domain_coverage"]={"status":"partial"}
                elif fault=="blocked_parent":
                    comparison["frontier"][0]["path"]=["open_b","blocked","fake_offer"]
                elif fault=="pass_as_blocked":
                    comparison["frontier"].append({"at":["open_a"],"kind":"blocked_branch"})
                elif fault=="sole_blocked":
                    comparison["frontier"]=comparison["frontier"][4:]
                else:
                    value["cleanup_failure"]={}
                with self.assertRaises(Refused):
                    select_hints(value)
        for bad in ("../run","a\nname","a,,b","a/a,a/a","a/","A"):
            with self.assertRaises(Refused):
                parse_hints(bad)

    def test_precise_motion_media_history_and_natural_judgment_scope(self):
        # These are the independent Hy producer's exact profile/scope pairs.
        # A natural-judgment label changes scheduling-source compatibility,
        # never the fresh evidence, accepted catalog or identity proof.
        natural = "clock_roi_and_natural_judgment_only"
        audio_natural = "audio_starts_clock_roi_and_natural_judgment_only"
        cases = (
            ("hy_live_control_identity_exploration", "semantic_state_only", "not_run", ()),
            ("hy_live_control_identity_audio_start_exploration", "semantic_and_audio_starts", "audio_starts_only", ()),
            ("hy_live_control_drag_exploration", "semantic_state_and_nine_config_track_values_only", "not_run", ()),
            ("hy_live_control_drag_and_audio_starts", "semantic_state_nine_config_tracks_and_audio_starts", "audio_starts_only", ()),
            ("hy_live_control_identity_motion", "semantic_state_and_logical_motion", "clock_roi_change_only", (natural,)),
            ("hy_live_control_drag_audio_motion", "semantic_state_nine_config_tracks_audio_starts_and_logical_motion",
             "audio_starts_and_clock_roi_change_only", (audio_natural,)),
            ("hy_live_control_audio_motion", "semantic_state_audio_starts_and_logical_motion",
             "audio_starts_and_clock_roi_change_only", (audio_natural,)),
            ("hy_live_control_drag_motion", "semantic_state_and_nine_config_tracks_and_logical_motion",
             "clock_roi_change_only", (natural,)),
        )
        expected = select_hints(self.report())
        all_media = {"not_run", "audio_starts_only", "clock_roi_change_only", "audio_starts_and_clock_roi_change_only",
                     natural, audio_natural, "clock_roi_natural_judgment_and_backdrop_copy_only",
                     "audio_starts_clock_roi_natural_judgment_and_backdrop_copy_only"}
        for profile, scope, historical, extra in cases:
            valid_media = {historical, *extra}
            for media in all_media:
                with self.subTest(profile=profile,media=media):
                    report = self.report()
                    report["comparison"]["profile"] = profile
                    report["native"].update(scope=scope, media_comparison=media)
                    if media in valid_media:
                        self.assertEqual(from_log(report_log(report)), expected)
                    else:
                        with self.assertRaises(Refused):
                            from_log(report_log(report))
            report["native"].update(scope="unrelated_scope",media_comparison=historical)
            with self.assertRaises(Refused):
                from_log(report_log(report))

    def test_current_bgm_hints_require_exact_optional_profile_scope(self):
        report=self.report(); expected=select_hints(report)
        report["comparison"]["profile"]="hy_live_control_drag_audio_motion_roles_bgm_slot"
        report["native"].update(scope="semantic_state_nine_config_tracks_audio_starts_and_logical_motion",
            media_comparison="audio_starts_clock_roi_and_natural_judgment_only",
            role_media_comparison="role_starts_only_source_identity_unverified",
            bgm_current_comparison="pre_action_current_menu_slot_playing_only")
        self.assertEqual(from_log(report_log(report)),expected)
        for value in (None,"source_identity",True):
            bad=deepcopy(report)
            if value is None: del bad["native"]["bgm_current_comparison"]
            else: bad["native"]["bgm_current_comparison"]=value
            with self.assertRaises(Refused): from_log(report_log(bad))
        report["comparison"]["profile"]="hy_live_control_drag_audio_motion_roles"
        with self.assertRaises(Refused): from_log(report_log(report))

    def test_role_hints_require_exact_owner_expanded_profile_scope_and_marker(self):
        report = self.report()
        expected = select_hints(report)
        role = "hy_live_control_drag_audio_motion_roles"
        report["comparison"]["profile"] = role
        report["native"].update(
            scope="semantic_state_nine_config_tracks_audio_starts_and_logical_motion",
            media_comparison="audio_starts_clock_roi_and_natural_judgment_only",
            role_media_comparison="role_starts_only_source_identity_unverified")
        self.assertEqual(from_log(report_log(report)), expected)
        for field, values in (
            ("profile", ("hy_live_control_audio_motion_roles", "hy_live_control_drag_audio_motion")),
            ("scope", ("semantic_state_only", None)),
            ("media_comparison", ("audio_starts_and_clock_roi_change_only", None)),
            ("role_media_comparison", (None, "role_source_identity_verified", "not_run", True)),
        ):
            for value in values:
                bad = deepcopy(report)
                part = bad["comparison"] if field == "profile" else bad["native"]
                if value is None:
                    del part[field]
                else:
                    part[field] = value
                with self.subTest(field=field, value=value), self.assertRaises(Refused):
                    from_log(report_log(bad))
        old = self.report()
        old["native"]["role_media_comparison"] = None
        with self.assertRaises(Refused):
            from_log(report_log(old))

    def test_generated_restart_replays_freshly_instead_of_importing_prior_results(self):
        # Actual shared explorer first produces a bounded frontier. A new
        # independent pair is then given *only* parser-selected path hints.
        graph={"shelf":{"enter_a":"a","enter_b":"b"},"a":{"inspect_a":"done"},
               "b":{"inspect_b":"done"},"done":{}}
        fixture=test_compare.CoveragePriorityTests()
        prior=fixture.run_graph(graph,max_edges=2,fair_branches=True)
        hints=from_log(report_log(envelope(prior)))
        self.assertEqual(set(hints),{("enter_a","inspect_a"),("enter_b","inspect_b")})
        fresh=fixture.run_graph(graph,max_edges=3,frontier_hints=hints,fair_branches=True)
        target=[row["path"] for row in fresh["results"] if len(row["path"])==2]
        self.assertEqual(len(target),1)
        self.assertIn(target[0],hints)
        self.assertEqual(fixture.executed[-2:],[("left",target[0]),("right",target[0])])
        self.assertTrue(any(row["path"] in hints for row in fresh["frontier"] if "path" in row))
        changed={"shelf":{"enter_a":"a"},"a":{"new_real_offer":"done"},"done":{}}
        fresh=fixture.run_graph(changed,max_edges=2,frontier_hints=hints,fair_branches=True)
        self.assertEqual([row["path"] for row in fresh["results"]],[(),("enter_a",),("enter_a","new_real_offer")])
        self.assertFalse(any(path in hints for _,path in fixture.executed))


if __name__=="__main__":
    unittest.main()
