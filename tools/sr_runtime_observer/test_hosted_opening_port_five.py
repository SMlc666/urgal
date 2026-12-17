"""Generated protected port-five admission and cleanup; never launch a role."""
from contextlib import nullcontext, redirect_stdout
import io
import os
from pathlib import Path
import unittest
from unittest.mock import Mock, patch

import hosted_opening_port_first_edge as first
import hosted_opening_port_five as five
import hosted_opening_port_seed as seed


def workflow_scope(raw):
    old,job=raw.rsplit("\n  port-seed:",1)
    guard=job.splitlines()[1]
    action=job.rsplit("\n      - name: Observe five owned port dialogue pairs after the modeled preseed",1)[-1]
    return (five.MODE not in old.split("\njobs:",1)[1] and five.MODE in guard
            and all(piece in guard for piece in ("github.repository == 'SMlc666/urgal'",
                     "github.ref == 'refs/heads/main'", "github.triggering_actor == github.repository_owner",
                     "github.actor == github.repository_owner","inputs.cache_only && inputs.diagnostic_nosync",
                     "!inputs.actor_effects","inputs.env12_arm == 'enabled'","inputs.drive_source == 'primary'"))
            and "environment: first-opening-approved" in job and "cache/save@" not in job
            and "upload-artifact@" not in job and "DRIVE_FILE_ID:" not in job and "restore-keys:" not in job
            and "cache-matched-key == steps.opening_cache_key.outputs.key" in job
            and job.index("Refuse to provision without the exact cache hit")<job.index("Install only the port")
            and ("if: inputs.mode == '"+five.MODE+"'") in action
            and "SR_OPENING_ORIGINAL_CACHE_MODE: restore" in action
            and ("hosted_opening_port_five.py "+five.MODE) in action)


class PortFiveProtectedTest(unittest.TestCase):
    def env(self):
        base="/synthetic/runner-temp"
        return {**seed.GITHUB_SCOPE,**seed.FIXED_OPTIONS,seed.KEY_NAME:"generated-only",
                "RUNNER_TEMP":base,"GODOT_BIN":f"{base}/yzk2godot-godot-4.7/{seed.GODOT_NAME}"}

    def test_exact_owner_main_and_separate_port_role(self):
        env=self.env()
        five.verify_scope(env,[five.MODE])
        for k in (*seed.GITHUB_SCOPE,*seed.FIXED_OPTIONS):
            with self.subTest(field=k),self.assertRaises(seed.Refused):
                five.verify_scope(dict(env,**{k:"wrong"}),[five.MODE])
        for k in ("SR_OPENING_DRIVE_FILE_ID","SR_OPENING_REFS_DRIVE_FILE_ID","SR_OPENING_NATIVE_PROBE",
                  "SR_OPENING_WORKER_STORY_PREFIX","SR_OPENING_ACTOR_EFFECTS","SR_OPENING_ENV12_ARM",
                  "SR_PRIVATE_PAIR_ROOT","SR_SEED_PART_1_SHA256","URGAL_TEST_FIRST_PIPE_ROLE",
                  "URGAL_TEST_FIRST_PIPE_BATCH","URGAL_SYNTH_TRACE","DISPLAY","XAUTHORITY","WINEARCH"):
            with self.subTest(extra=k),self.assertRaisesRegex(seed.Refused,"extra_scope_refused"):
                five.verify_scope(dict(env,**{k:""}),[five.MODE])
        for args in ([],[seed.MODE],[first.MODE],["story-original-five-virtual"],[five.MODE,"--game","other"]):
            with self.assertRaisesRegex(seed.Refused,"mode_refused"):
                five.verify_scope(env,args)

    def test_workflow_conditions_do_not_allow_alt_role_source_or_cache_miss(self):
        source=(five.ROOT/".github/workflows/manual-opening-draft.yml").read_text("utf-8")
        self.assertTrue(workflow_scope(source))
        start=source.rindex("\n  port-seed:")
        head,job=source[:start],source[start:]
        for a,b in (("inputs.cache_only && inputs.diagnostic_nosync","inputs.cache_only || inputs.diagnostic_nosync"),
                    ("cache-matched-key == steps.opening_cache_key.outputs.key","cache-matched-key != steps.opening_cache_key.outputs.key"),
                    ("github.triggering_actor == github.repository_owner","github.triggering_actor != github.repository_owner"),
                    ("if: inputs.mode == '"+five.MODE+"'","if: inputs.mode != '"+five.MODE+"'")):
            with self.subTest(a=a):
                self.assertFalse(workflow_scope(head+job.replace(a,b)))

    def test_failed_source_and_temp_disposal_cannot_publish_success(self):
        for failed in ("source","disposal"):
            with self.subTest(failed=failed):
                holder=Mock()
                holder.__enter__=Mock(return_value="/synthetic/private")
                holder.__exit__=Mock(return_value=None,side_effect=OSError("internal path") if failed=="disposal" else None)
                rejected=failed=="source"
                with patch.object(Path,"resolve",autospec=True,side_effect=lambda p,**_:p),\
                     patch.object(Path,"is_dir",return_value=True),patch.object(Path,"is_file",return_value=True),\
                     patch.object(os,"access",return_value=True),patch.object(os,"umask"),\
                     patch.object(five.tempfile,"TemporaryDirectory",return_value=holder),\
                     patch.object(seed,"prepare",return_value=Path("/synthetic/private/game"),
                                  side_effect=seed.Refused("cache_unverified") if rejected else None),\
                     patch.object(five,"run_owned",return_value="five_edges_observed") as child:
                    with self.assertRaises(seed.Refused if rejected else OSError):
                        five.run(self.env(),[five.MODE])
                    self.assertEqual(child.call_count,0 if rejected else 1)

    def test_dedicated_child_report_requires_successful_exit_and_disposal(self):
        for failure in ("none","editor","timeout","other_role","dirty","private_extra","terminal_clicked"):
            with self.subTest(failure=failure):
                obs=Mock()
                output=io.BytesIO()
                env={"PATH":"/usr/bin:/bin"}

                def child(observed,args,env_arg,timeout,**kw):
                    self.assertIs(observed,obs)
                    self.assertIs(env_arg,env)
                    if not kw:
                        self.assertEqual(timeout,80)
                        self.assertIn("--editor",args)
                        self.assertNotIn("--game",args)
                        return 1 if failure=="editor" else 0
                    self.assertEqual(timeout,240)
                    self.assertIn(str(five.FIXTURE),args)
                    self.assertEqual(args[-4:],["--game","/synthetic/private/game","--xvfb","/usr/bin/Xvfb"])
                    out={"other_role":first.SUCCESS,"private_extra":five.SUCCESS+b"private content",
                         "terminal_clicked":five.SUCCESS.replace(b"TERMINAL_INPUT=NONE",b"TERMINAL_INPUT=ONE")}
                    kw["stdout"].write(out.get(failure,five.SUCCESS))
                    return 124 if failure=="timeout" else 0

                with patch.object(five,"matrix_has_no_children",return_value=True),\
                     patch.object(five,"matrix_drain_adopted_children",
                                  side_effect=["confirmed","unverified" if failure=="dirty" else "confirmed"]) as drained,\
                     patch.object(five,"private_child",side_effect=child) as launch,\
                     patch.object(seed,"handle_cancel",return_value=nullcontext()),\
                     patch.object(seed,"private_env",return_value=env),\
                     patch.object(five.tempfile,"TemporaryFile",return_value=output):
                    result=five.run_owned(Path("/synthetic/private"),Path("/synthetic/private/game"),
                                          Path("/synthetic/godot"),obs)
                self.assertEqual(launch.call_count,1 if failure=="editor" else 2)
                self.assertEqual(drained.call_count,launch.call_count)
                self.assertEqual(result,"five_edges_observed" if failure=="none" else {
                    "editor":"editor_bootstrap_unverified","dirty":"owned_children_unverified"}.get(failure,"five_edges_unverified"))

    def test_allowlisted_failure_and_fixed_public_scope(self):
        tag=b"PORT_A01_FIVE_LIVE=NOT_RUN stage=port_batch_retirement\n"
        self.assertEqual(five.verified_result(2,tag),"terminal_or_retirement_unverified")
        self.assertEqual(five.verified_result(0,tag),"five_edges_unverified")
        self.assertEqual(five.verified_result(2,b"PORT_A01_FIVE_LIVE=NOT_RUN stage=batch_trace_order\n"),
                         "input_or_transport_unverified")
        self.assertEqual(five.verified_result(2,b"PORT_A01_FIVE_LIVE=NOT_RUN stage=private_malformed"),"five_edges_unverified")
        for ok in (True,False):
            with patch.object(five,"run",return_value="five_edges_observed" if ok else "five_edges_unverified"),\
                 redirect_stdout(io.StringIO()) as out:
                self.assertEqual(five.main(),0 if ok else 2)
            self.assertIn("ORIGINAL_PAIR=NOT_RUN",out.getvalue())
            self.assertEqual("PRESEED=MODELED PORT_GRAPHICAL=OBSERVED VERIFIED_PAIRS=5 TERMINAL_INPUT=NONE" in out.getvalue(),ok)

    def test_exact_failure_only_schema_and_public_output(self):
        base=b"PORT_A01_FIVE_LIVE=NOT_RUN stage=batch_trace_order"
        row=base+b" phase=down_receipt edge=2 reason=trace_same_marker_tick\n"
        failure=five.verified_result(2,row)
        self.assertEqual(failure[0],"input_or_transport_unverified")
        self.assertEqual(five.verified_result(2,base+b"\n"),"input_or_transport_unverified")
        for rc,report in ((0,row),(124,row),(2,row+row),(2,row.replace(b"edge=2",b"edge=6")),
                          (2,row.replace(b" edge=2",b"")),
                          (2,row.replace(b"down_receipt",b"down_arm")),
                          (2,row.replace(b"batch_trace_order",b"batch_trace_late")),
                          (2,row.replace(b"down_receipt",b"role_teardown")),
                          (2,row.replace(b"trace_same_marker_tick",b"secret_path_or_token"))):
            with self.subTest(report=report,rc=rc):
                self.assertEqual(five.verified_result(rc,report),"five_edges_unverified")
        with patch.object(five,"run",return_value=failure),redirect_stdout(io.StringIO()) as out:
            self.assertEqual(five.main(),2)
        self.assertEqual(out.getvalue(),
            "OPENING_STORY_PORT_FIVE=NOT_RUN STAGE=input_or_transport_unverified PRESEED=NOT_RUN "
            "PORT_GRAPHICAL=NOT_RUN ORIGINAL_PAIR=NOT_RUN DETAIL_PHASE=down_receipt DETAIL_EDGE=2 "
            "DETAIL_REASON=trace_same_marker_tick\n")

    def test_port_five_tick_barrier_fixed_refusal_reasons(self):
        for phase,tag,reason in (
            ("up_arm","batch_trace_tick_barrier_unobserved","trace_tick_progress_unverified"),
            ("up_send","batch_trace_tick_barrier_dispatch","trace_dispatch_unverified"),
            ("up_send","batch_trace_tick_barrier_early_delivery","trace_before_dispatch"),
            ("up_receipt","batch_trace_tick_barrier_stale_delivery","trace_before_tick_floor"),
        ):
            with self.subTest(tag=tag):
                report=(f"PORT_A01_FIVE_LIVE=NOT_RUN stage={tag} phase={phase} edge=2 reason={reason}\n").encode()
                stage,detail=five.verified_result(2,report)
                self.assertEqual(stage,"input_or_transport_unverified")
                self.assertEqual((detail.phase,detail.edge,detail.reason),(phase,2,reason))
                self.assertEqual(five.verified_result(0,report),"five_edges_unverified")


    def test_stale_detail_scope_and_legacy_report(self):
        tag=b"PORT_A01_FIVE_LIVE=NOT_RUN stage=readback_stale"
        legacy=tag+b" phase=fresh_approval edge=1 reason=approval_unverified\n"
        self.assertEqual(five.verified_result(2,legacy)[1].phase,"fresh_approval")
        parts=tag+b" phase=fresh_preflight edge=1 reason=approval_age_unverified\n"
        stage,detail=five.verified_result(2,parts)
        self.assertEqual(stage,"five_edges_unverified")
        self.assertEqual((detail.phase,detail.edge,detail.reason),
                         ("fresh_preflight",1,"approval_age_unverified"))
        for row in (parts.replace(b"fresh_preflight",b"fresh_authorize"),
                    parts.replace(b"fresh_preflight",b"down_send"),
                    parts.replace(b"readback_stale",b"permission_unverified"),
                    parts.replace(b"approval_age_unverified",b"time_over_55ms"),
                    parts.replace(b"edge=1",b"edge=0")):
            self.assertEqual(five.verified_result(2,row),"five_edges_unverified")


    def test_torn_target_detail_keeps_stage_and_requires_target_scope(self):
        legacy=(b"PORT_A01_FIVE_LIVE=NOT_RUN stage=port_live_torn phase=target_pixels "
                b"edge=4 reason=readback_unverified\n")
        self.assertEqual(five.verified_result(2,legacy)[0],"seed_or_target_unverified")
        row=legacy.replace(b"readback_unverified",b"target_publish_within_inner")
        stage,detail=five.verified_result(2,row)
        self.assertEqual(stage,"seed_or_target_unverified")
        self.assertEqual((detail.phase,detail.edge,detail.reason),
                         ("target_pixels",4,"target_publish_within_inner"))
        for bad in (row.replace(b"target_pixels",b"fresh_preflight"),
                    row.replace(b"port_live_torn",b"port_live_drawable"),
                    row.replace(b"target_publish_within_inner",b"actor_batch_wait_1240"),
                    row.replace(b" edge=4",b"")):
            self.assertEqual(five.verified_result(2,bad),"five_edges_unverified")

    def test_child_detail_can_only_escape_after_confirmed_cleanup(self):
        obs=Mock()
        for clean in (True,False):
            report=io.BytesIO(b"PORT_A01_FIVE_LIVE=NOT_RUN stage=port_batch_process_exit"
                              b" phase=process_exit reason=retirement_unverified\n")
            with patch.object(five,"matrix_has_no_children",return_value=True),\
                 patch.object(five,"matrix_drain_adopted_children",
                              side_effect=["confirmed","confirmed" if clean else "unverified"]),\
                 patch.object(five,"private_child",side_effect=[0,2]),\
                 patch.object(seed,"private_env",return_value={"PATH":"/usr/bin:/bin"}),\
                 patch.object(seed,"handle_cancel",return_value=nullcontext()),\
                 patch.object(five.tempfile,"TemporaryFile",return_value=report):
                result=five.run_owned(Path("/synthetic/private"),Path("/synthetic/private/game"),
                                      Path("/synthetic/godot"),obs)
            if clean:
                self.assertEqual(result[0],"terminal_or_retirement_unverified")
                self.assertEqual(result[1].phase,"process_exit")
            else:
                self.assertEqual(result,"owned_children_unverified")


if __name__=="__main__":
    unittest.main()
